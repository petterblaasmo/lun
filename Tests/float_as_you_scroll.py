#!/usr/bin/env python3
"""Float Videos as You Scroll, on the site card (ScrolledPast.swift), in a
hidden probe.

Build first (`./build.sh`), then `python3 Tests/float_as_you_scroll.py`.
Needs ffmpeg for the film: half a minute, with a sound track of silence.
`--app PATH` or `LUN_APP` runs another build.

The page is drawn as if seen (the bench's `seam`), which also answers what it
said ("past": true, scrolled past its video, false, back at it) and what is
out ("pictured", "scrolledOut"). NOTHING MAY COME UP ON THE SCREEN: a test
run sends out only a video dressed up for it (`dress`), whose picture in
picture is a word it remembers (ScrolledPast.out). What macOS's own window
does, where it flies from and its two buttons, is by hand.

Checked: a site not chosen gets nothing in its pages; chosen with the video
playing, 42% scrolled away it stays and 47% it goes, once, from just inside
the edge it left by; back in sight it is home; a fling past it says nothing;
paused, it stays, and played again out of sight it goes. Out, it stays out
across another tab, the app left and come back to, and its own tab still
scrolled past; ⇧⌘P brings it home and the page to it, and it goes again only
once it has been seen. Another film in the same player, a reload, and back
from another page all go on working, the watch in the page once. A page that
docks its video itself is left to it. A private tab, a site with Don't Float
Videos Here, a film in a frame and a muted one say nothing. Let go, the one
out is home and nothing more is said.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

if "--app" in sys.argv:
    sv.APP = str(Path(sys.argv[sys.argv.index("--app") + 1]).resolve())
elif os.environ.get("LUN_APP"):
    sv.APP = os.environ["LUN_APP"]
sv.use("float-as-you-scroll")

FILMS = {}
FILM = "<video {} playsinline loop src=/{}.mp4></video>"
PAGE = """<!doctype html><meta charset=utf-8><title>{title}</title>
<style>body{{margin:0;background:#fff}}video{{width:640px;height:360px;display:block;background:#000}}
#place{{height:360px}}#words{{height:4000px}}.dock{{position:fixed;right:8px;bottom:8px;width:640px}}</style>
<div id=place><div id=player>{film}</div></div><div id=words>words</div><script>{script}</script>"""
# The page's own way of keeping its film in sight: docked in the corner as it
# goes out, LATE ms on, and put back as its place comes in again.
DOCKS = """var player=document.getElementById('player'),place=document.getElementById('place'),late=null,shut=false;
addEventListener('scroll',function(){var gone=place.getBoundingClientRect().bottom<180;clearTimeout(late);
if(!gone){player.className='';shut=false;return}
late=setTimeout(function(){if(!shut)player.className='dock'},LATE)});
function shutDock(){shut=true;player.className=''}"""
PAGES = {
    "/film": dict(title="film", film=FILM.format("", "one"), script=""),
    "/muted": dict(title="muted", film=FILM.format("muted", "one"), script=""),
    "/docks": dict(title="docks", film=FILM.format("", "one"), script=DOCKS.replace("LATE", "0")),
    "/docks-late": dict(title="docks late", film=FILM.format("", "one"), script=DOCKS.replace("LATE", "700")),
    "/other": dict(title="other", film="", script=""),
}


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlparse(self.path).path
        if path.endswith(".mp4") and path[1:-4] in FILMS:
            film = FILMS[path[1:-4]]
            start, end = 0, len(film) - 1
            header = self.headers.get("Range", "")
            partial = header.startswith("bytes=")
            if partial:
                first, _, last = header[6:].partition("-")
                start, end = int(first or 0), min(int(last), end) if last else end
            body, kind = film[start:end + 1], "video/mp4"
            self.send_response(206 if partial else 200)
            self.send_header("Accept-Ranges", "bytes")
            if partial:
                self.send_header("Content-Range", f"bytes {start}-{end}/{len(film)}")
        else:
            page = PAGES.get(path)
            if path == "/framed":
                page = dict(title="framed", script="", film=f"<iframe width=640 height=360 allow=autoplay "
                            f"src='http://localhost:{self.server.server_port}/film'></iframe>")
            body, kind = PAGE.format(**(page or PAGES["/other"])).encode(), "text/html"
            self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *args):
        pass


# Its picture in picture a word it remembers, as Lun's world sees it: WebKit's
# own is never asked for. It says a moment later that it went, as WebKit does,
# unless the test has it say nothing.
DRESS = """(function () {
  var v = document.querySelector('video');
  if (Object.prototype.hasOwnProperty.call(v, 'webkitSetPresentationMode')) return true;
  window.__from = [];
  Object.defineProperties(v, {
    webkitPresentationMode: { value: 'inline', writable: true },
    webkitSupportsPresentationMode: { value: function () { return true; } },
    webkitSetPresentationMode: { value: function (mode) {
      if (mode !== 'inline') window.__from.push(Math.round(this.getBoundingClientRect().top));
      this.webkitPresentationMode = mode;
      if (window.__silent) return;
      var v = this;
      setTimeout(function () { v.dispatchEvent(new Event('webkitpresentationmodechanged')); }, 300);
    } }
  });
  return true;
})()"""
BOX = "(function(){var b=document.querySelector('video').getBoundingClientRect();return [b.top,b.bottom,innerHeight]})()"
WATCHED = "!!window.__officePast"


def films(folder):
    ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
    if not os.path.exists(ffmpeg):
        sys.exit("Tests/float_as_you_scroll.py needs ffmpeg to make its film")
    for name, source in [("one", "testsrc=size=640x360:rate=15"), ("two", "testsrc2=size=640x360:rate=15")]:
        file = Path(folder, name + ".mp4")
        subprocess.run([ffmpeg, "-loglevel", "error", "-y", "-f", "lavfi", "-i", source, "-f", "lavfi", "-i",
                        "anullsrc=r=44100:cl=mono", "-t", "30", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac",
                        "-movflags", "+faststart", str(file)], check=True)
        FILMS[name] = file.read_bytes()


def main():
    folder = tempfile.mkdtemp(prefix="lun-scroll-")
    films(folder)
    server = ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_port}"
    t = sv.T()
    said = []

    def seam(wait=0.6, **f):
        return sv.cmd({"do": "seam", "wait": wait, **f})

    def news(wait=0.6, **f):
        """What the pages said since the last look, and how things stand."""
        s = seam(wait, **f)
        new = s["past"][len(said):]
        said.extend(new)
        return new, s

    def world(tab, js):
        return sv.cmd({"do": "eval", "id": tab, "js": js, "world": "search"}).get("value")

    def scroll(tab, y, wait=0.6):
        sv.ev(tab, f"window.scrollTo(0, {y}); 0")
        return news(wait)

    def start(tab):
        """The page in front drawn, its film dressed up and playing."""
        seam(0.1, drawn=True, visible=True, parked=False)
        for _ in range(60):
            if sv.ev(tab, "document.querySelector('video').play(); document.querySelector('video').readyState >= 2 && !document.querySelector('video').paused") is True:
                break
            time.sleep(0.1)
        world(tab, DRESS)
        return news(0.5)

    def mode(tab):
        return world(tab, "document.querySelector('video').webkitPresentationMode")

    try:
        sv.setup(**{"float.leave": True, "autoplay.127.0.0.1": True, "autoplay.localhost": True,
                    "scrollfloat.localhost": True, "nofloat.localhost": True})
        sv.launch()
        sv.cmd({"do": "window"}); time.sleep(1)
        other = sv.sp("open", url=f"{base}/other")["resultID"]
        tab = sv.sp("open", url=f"{base}/film")["resultID"]
        sv.cmd({"do": "select", "id": tab}); time.sleep(1)

        _, s = start(tab)
        t.ok("the film plays", s["playing"] is True, s["playing"])
        new, _ = scroll(tab, 2000)
        t.ok("a site not chosen: nothing said, and nothing in its page", new == [] and world(tab, WATCHED) is False, new)
        scroll(tab, 0)

        new, s = news(scrolls=True)
        t.ok("chosen with the film playing: watched at once, and it stays in sight", new == [] and world(tab, WATCHED) is True and not s["pictured"], (new, s["pictured"]))
        new, _ = scroll(tab, 150)
        t.ok("42% scrolled away, it stays", new == [], new)
        world(tab, "window.__silent = true")
        new, s = scroll(tab, 170)
        t.ok("47%, it goes", new == [True] and s["scrolledOut"] is True and mode(tab) == "picture-in-picture", (new, s["scrolledOut"], mode(tab)))
        new, s = scroll(tab, 2000, 2.2)
        t.ok("further, it isn't said again", new == [] and s["scrolledOut"] is True, new)
        new, s = scroll(tab, 0)
        t.ok("in sight again, it is home", new == [False] and s["pictured"] == "" and mode(tab) == "inline", (new, s["pictured"], mode(tab)))
        world(tab, "window.__from = []; 0")
        new, s = scroll(tab, 3000, 2.2)
        style = sv.ev(tab, "document.querySelector('video').getAttribute('style') || ''")
        t.ok("it leaves from just inside the edge, and no trace of that is left",
             world(tab, "window.__from") == [0] and "transl" not in style and "transi" not in style and sv.ev(tab, BOX)[1] < 0,
             (world(tab, "window.__from"), style))
        t.ok("nor was it taken for back in sight", new == [True] and s["scrolledOut"] is True, new)
        world(tab, "window.__silent = false")
        scroll(tab, 0)

        sv.ev(tab, "window.scrollTo(0, 2000); setTimeout(function(){window.scrollTo(0, 0)}, 100); 0")
        new, _ = news(0.8)
        t.ok("a fling past it and back says nothing", new == [], new)
        sv.ev(tab, "document.querySelector('video').pause(), 1")
        new, _ = scroll(tab, 2000)
        t.ok("paused, it stays", new == [], new)
        sv.ev(tab, "document.querySelector('video').play(), 1")
        new, s = news()
        t.ok("played again out of sight, it goes", new == [True] and s["scrolledOut"] is True, new)

        # Out, and its tab left.
        sv.cmd({"do": "select", "id": other})
        new, s = news(1.2)
        t.ok("its tab left: still out, and in no second window", s["scrolledOut"] is True and s["showing"] is False and mode(tab) == "picture-in-picture", (new, s["pictured"], s["showing"]))
        sv.cmd({"do": "select", "id": tab})
        new, s = news(1)
        t.ok("back, still scrolled past it: still out", new == [] and s["scrolledOut"] is True and mode(tab) == "picture-in-picture", (new, s["pictured"]))
        _, s = news(0.6, app="left"); _, back = news(0.6, app="back")
        t.ok("Lun left and come back to: still out", s["scrolledOut"] is True and back["scrolledOut"] is True, (s["pictured"], back["pictured"]))

        # By hand.
        sv.cmd({"do": "float", "action": "lift", "wait": 0.2})
        home, _ = news(0.1)
        new, s = news(1.5)
        box = sv.ev(tab, BOX)
        t.ok("⇧⌘P: home, and the page goes to it", s["pictured"] == "" and s["showing"] is False and mode(tab) == "inline" and box[0] >= 0 and box[1] <= box[2], (s["pictured"], box))
        t.ok("seen again, it is ready to go again", home + new == [False], home + new)
        new, s = scroll(tab, 2000)
        t.ok("and does", new == [True] and s["scrolledOut"] is True, new)
        # Closed there with the cross: WebKit puts it back in the page.
        world(tab, "document.querySelector('video').webkitPresentationMode = 'inline'; 0")
        sv.ev(tab, "document.querySelector('video').pause(); document.querySelector('video').play(); 1")
        new, s = scroll(tab, 2600)
        t.ok("closed there, it stays in the page as you read on", new == [] and mode(tab) == "inline", new)
        scroll(tab, 0)

        # The page goes on without a load, reloads, and is come back to.
        sv.ev(tab, "var v=document.querySelector('video'); v.src='/two.mp4'; v.play(); 1")
        new, _ = news(1)
        t.ok("another film in the same player: nothing while in sight", new == [], new)
        new, s = scroll(tab, 2000)
        t.ok("scrolled past, it goes", new == [True] and s["scrolledOut"] is True, new)
        sv.ev(tab, "location.reload(); 1")
        time.sleep(1.5)
        new, s = start(tab)
        t.ok("a reload: what was out is over", s["pictured"] == "", (new, s["pictured"]))
        scroll(tab, 0)
        new, s = scroll(tab, 2000)
        t.ok("and the new page's film goes as well", new[-1:] == [True] and s["scrolledOut"] is True, new)
        sv.ev(tab, "window.__here = 1; location.href = '/other'; 1")
        time.sleep(1.5)
        _, s = news(0.3)
        t.ok("on to another page: over", s["pictured"] == "", s["pictured"])
        sv.ev(tab, "history.back(); 1")
        time.sleep(1.5)
        kept = sv.ev(tab, "window.__here === 1")
        # WebKit ends picture in picture as it keeps a page; the dressed one has to be told.
        if kept:
            world(tab, "document.querySelector('video').webkitPresentationMode = 'inline'; 0")
        new, _ = start(tab)
        t.ok(f"back again ({'the page as it was' if kept else 'loaded anew'}): nothing goes by itself", new == [], new)
        scroll(tab, 0)
        new, s = scroll(tab, 2000)
        t.ok("scrolled past, said once: one watch", new == [True] and s["scrolledOut"] is True, new)

        # Let go on the card, with the film out and not yet landed.
        world(tab, "window.__silent = true"); scroll(tab, 0)
        new, s = scroll(tab, 2000)
        flying = world(tab, "!!(window.__was = window.__officePast) && window.__was.flying")
        t.ok("once more, and it is on its way", new == [True] and s["scrolledOut"] is True and flying is True, (new, flying))
        new, s = news(scrolls=False)
        t.ok("let go on the card: home at once", s["pictured"] == "" and mode(tab) == "inline" and world(tab, WATCHED) is False, s["pictured"])
        late, _ = news(1.8)
        t.ok("nor is anything said as it lands", late == [], late)
        scroll(tab, 0)
        new, _ = scroll(tab, 2000)
        t.ok("and nothing more is said", new == [], new)
        news(scrolls=True)

        # A page that keeps its film in sight itself.
        sv.cmd({"do": "go", "id": tab, "url": f"{base}/docks"}); time.sleep(1.2); start(tab)
        new, s = scroll(tab, 2000, 0.9)
        t.ok("a page that docks its film: left to it", new == [] and s["pictured"] == "", new)
        sv.ev(tab, "shutDock(); 1")
        new, s = news(0.9)
        t.ok("its dock closed: no other in its place", new == [] and s["pictured"] == "", new)
        sv.cmd({"do": "go", "id": tab, "url": f"{base}/docks-late"}); time.sleep(1.2); start(tab)
        new, s = scroll(tab, 2000, 1.6)
        t.ok("one that docks it late: home into the dock", new == [True, False] and s["pictured"] == "", new)
        scroll(tab, 0)
        new, s = scroll(tab, 2000, 1.6)
        t.ok("and left to it from then on", new == [] and s["pictured"] == "", new)

        # Nothing of it where it isn't wanted.
        for name, url in [("a muted film", f"{base}/muted"), ("a film in a frame", f"{base}/framed"),
                          ("Don't Float Videos Here", f"http://localhost:{server.server_port}/film")]:
            sv.cmd({"do": "go", "id": tab, "url": url}); time.sleep(1.2)
            if name != "a film in a frame":
                start(tab)
            new, s = scroll(tab, 2000, 0.9)
            t.ok(f"{name}: nothing said", new == [] and s["pictured"] == "", new)
        sv.sp("private")
        shy = next(x["id"] for x in sv.cmd({"do": "tabs"})["tabs"] if x["active"])
        sv.cmd({"do": "go", "id": shy, "url": f"{base}/film"}); time.sleep(1.2); start(shy)
        new, s = scroll(shy, 2000, 0.9)
        t.ok("a private tab: nothing said, and nothing in its page", new == [] and world(shy, WATCHED) is False, new)
        seam(0.1, real=True)
    finally:
        t.done()
        sv.finish()
        server.shutdown()
        shutil.rmtree(folder, ignore_errors=True)
    sys.exit(1 if t.failed else 0)


if __name__ == "__main__":
    main()
