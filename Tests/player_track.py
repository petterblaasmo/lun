#!/usr/bin/env python3
"""Who is playing in the sidebar's player, its Next and Previous, and no row
that comes and goes as a video floats, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/player_track.py`; `--app PATH`
runs another build. Needs ffmpeg for the video. The app starts hidden in a
world of its own (split_view.use), is driven through ./bench's socket and
quit, and nothing is shown. The rows are read, and their buttons pressed,
through the bench's `player`.

NOTHING HERE MAY BE HEARD: every sound is a track of silence, and every tab
that plays is muted first with its speaker.

Two pages each say what they play (navigator.mediaSession: title, artist,
covers) and take Next and Previous, one through an <audio> in the page, one
through a `new Audio()` out of a script's reach, as music sites have it.
"""
import json
import shutil
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler
from pathlib import Path
from urllib.parse import parse_qs, urlparse

sys.path.insert(0, str(Path(__file__).resolve().parent))
import copy_apart  # noqa: E402
import split_view as sv  # noqa: E402

sv.use("player-track")
if "--app" in sys.argv:
    sv.APP = str(Path(sys.argv[sys.argv.index("--app") + 1]).resolve())
    copy_apart.check(sv.APP)
FOLDER = Path(tempfile.mkdtemp(prefix="lun-player-track-"))
FILES = {}
ASKED = []

# Three tracks and what the page says of each. Red, green and blue covers,
# the one in reach never the largest: that is a blob, for the page alone.
# Each page's have addresses of their own, as Lun keeps the ones it has had.
PLAYER = """<!doctype html><meta charset=utf-8><title>Fjell Radio</title><body><script>
var tracks = [['Nattog', 'Ada Vik', 'red'], ['Morild', 'Bo Lie', 'green'], ['Tindesang', 'Cato Moe', 'blue']];
var at = 0, calls = [], reach = REACH;
var a = reach ? document.body.appendChild(document.createElement('audio')) : new Audio();
function play(n) {
  at = (n + 3) % 3; a.src = '/silence.m4a?' + at + '.' + calls.length;
  a.play().then(function () { calls.push('ok'); }, function (e) { calls.push(e.name); });
  navigator.mediaSession.metadata = new MediaMetadata({ title: tracks[at][0], artist: tracks[at][1], artwork: [
    { src: 'blob:' + location.origin + '/nothing', sizes: '1024x1024', type: 'image/png' },
    { src: '/' + tracks[at][2] + '.png?WHERE16', sizes: '16x16', type: 'image/png' },
    { src: '/' + tracks[at][2] + '.png?WHERE96', sizes: '96x96', type: 'image/png' },
    { src: '/' + tracks[at][2] + '.png?WHERE512', sizes: '512x512', type: 'image/png' }] });
}
navigator.mediaSession.setActionHandler('nexttrack', function (d) {
  calls.push(d.action + (navigator.userActivation && navigator.userActivation.isActive ? ' by hand' : '')); play(at + 1); });
navigator.mediaSession.setActionHandler('previoustrack', function (d) { calls.push(d.action); play(at - 1); });
</script>"""
PLAIN = "<!doctype html><meta charset=utf-8><title>Only sound</title><audio id=a src=/silence.m4a></audio>"
VIDEO = """<!doctype html><meta charset=utf-8><title>film</title><style>body{margin:0}</style>
<video id=a src=/film.mp4 playsinline style="width:640px;height:360px;display:block"></video>"""


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlparse(self.path).path
        page = {"/reach": PLAYER.replace("REACH", "true").replace("WHERE", "reach"),
                "/apart": PLAYER.replace("REACH", "false").replace("WHERE", "apart"),
                "/plain": PLAIN, "/film": VIDEO}.get(path)
        name = path.strip("/")
        if page is None and name in FILES:
            return self.file(name)
        data = (page or f"<!doctype html><title>{name}</title><p>{name}").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def file(self, name):
        if name.endswith(".png"):
            ASKED.append((self.path, self.headers.get("Cookie")))
        kind, data = FILES[name]
        start, end = 0, len(data) - 1
        header = self.headers.get("Range", "")
        partial = header.startswith("bytes=")
        if partial:
            first, _, last = header[6:].partition("-")
            start = int(first or 0)
            end = min(int(last), end) if last else end
        chunk = data[start:end + 1]
        self.send_response(206 if partial else 200)
        self.send_header("Content-Type", kind)
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Set-Cookie", "seen=1")
        self.send_header("Content-Length", str(len(chunk)))
        if partial:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.end_headers()
        try:
            self.wfile.write(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *args):
        pass


sv.srv.RequestHandlerClass = H


def make():
    """The silent sound, the film with a silent track, and the covers."""
    def ffmpeg(name, kind, *args):
        path = FOLDER / name
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", *args, str(path)], check=True)
        FILES[name] = (kind, path.read_bytes())
    silence = ["-f", "lavfi", "-i", "anullsrc=r=44100:cl=stereo"]
    ffmpeg("silence.m4a", "audio/mp4", *silence, "-t", "90", "-c:a", "aac", "-movflags", "+faststart")
    ffmpeg("film.mp4", "video/mp4", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=25", *silence, "-t", "60",
           "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-movflags", "+faststart")
    for colour in ["red", "green", "blue"]:
        # Wider than high, as a film's still is: drawn cut square.
        ffmpeg(f"{colour}.png", "image/png", "-f", "lavfi", "-i", f"color=c={colour}:s=160x90", "-frames:v", "1")


t = sv.T()


def player(**f): return sv.cmd({"do": "player", **f})
def tab(id): return next((x for x in sv.cmd({"do": "tabs"})["tabs"] if x["id"] == id), {})
def select(id): sv.cmd({"do": "select", "id": id}); time.sleep(0.6)


def until(check, within=12, every=0.2):
    end = time.time() + within
    while time.time() < end:
        got = check()
        if got: return got
        time.sleep(every)
    return check()


def start(path, js):
    """A page picked so it starts on screen, muted, then played."""
    id = sv.page(path)
    select(id)
    sv.cmd({"do": "wait", "id": id, "seconds": 5})
    assert sv.cmd({"do": "mute", "id": id}).get("muted") is True
    sv.ev(id, js + "; 1")
    t.ok(f"{path}: it plays", until(lambda: tab(id).get("noisy")), tab(id))
    return id


def watch(leave, seconds=2.5):
    """The rows from the moment a tab is left, as often as they can be read."""
    seen, stop = [], threading.Event()

    def look():
        began = time.time()
        while not stop.is_set():
            seen.append((round(time.time() - began, 3), player()["tabs"]))
            time.sleep(0.004)
    thread = threading.Thread(target=look)
    thread.start()
    try:
        said = leave()
        time.sleep(max(0, seconds - 2))
    finally:
        stop.set()
        thread.join()
    return seen, said


def flashes():
    # The other tab first: a new one comes on screen, and the film would have
    # been left, and floated, before anybody looked.
    other = sv.page("other")
    film = start("film", "document.getElementById('a').play()")
    t.ok("the film is on screen", sv.sp("state")["activeID"] == film and not sv.cmd({"do": "float", "action": "showing"})["showing"])
    # Busy for a moment as it is left, as a site's page often is: its answer
    # comes late, and so did the end of the flash.
    sv.ev(film, "setTimeout(function () { var end = Date.now() + 700; while (Date.now() < end); }, 100); 1")
    time.sleep(0.2)
    seen, said = watch(lambda: sv.cmd({"do": "float", "action": "leave", "to": other, "wait": 2}))
    t.ok("a video left: it floats", said.get("showing") is True and said.get("floating") == film, said)
    rows = [at for at, tabs in seen if film in tabs]
    print(f"      {len(seen)} looks in {seen[-1][0]} s; a row for it in {len(rows)}, from {rows[:1]} to {rows[-1:]}")
    t.ok("a video left: no row of it, not for a moment", len(seen) > 20 and not rows, rows[:5])
    select(film)
    t.ok("back in its tab", sv.cmd({"do": "float", "action": "showing"})["showing"] is False)
    sv.ev(film, "document.getElementById('a').pause(); 1")
    sv.sp("close", id=film)

    sound = start("plain", "document.getElementById('a').play()")
    select(other)
    t.ok("only sound: its row comes", until(lambda: player()["tabs"] == [sound], within=4), player())
    row = player()["rows"][0] if "rows" in player() else {}
    # No title from the page: the row has the tab's.
    t.ok("only sound: nothing of a track, no buttons",
         row.get("title") == "" and row.get("artist") == "" and row.get("cover") == "" and row.get("takes") == [], row)
    sv.sp("close", id=sound)
    return other


def row(id):
    """What the row of one tab shows."""
    got = player()
    return dict(zip(got["tabs"], got.get("rows", []))).get(id, {})


def shows(id, title, artist, colour, within=8):
    """Its row on that track, cover and all: the cover's colour, near enough
    as a colour space on the way shifts it."""
    def there():
        now = row(id)
        said = now.get("cover", "")
        parts = [int(said[i:i + 2], 16) for i in (0, 2, 4)] if len(said) == 6 else [0, 0, 0]
        strongest = ["red", "green", "blue"][parts.index(max(parts))] if max(parts) > 90 else ""
        return now.get("title") == title and now.get("artist") == artist and strongest == colour
    return bool(until(there, within))


def covers():
    """The covers Lun asked for. WebKit asks too, for the system's own Now
    Playing: the largest, with the page's cookies."""
    return [one for one in ASKED if not one[0].endswith("512")]


def calls(id): return sv.ev(id, "calls.join()") or ""


def tracks(path, other):
    ASKED.clear()
    id = start(path, "play(0)")
    t.ok(f"{path}: nothing asked for with no row", not covers(), ASKED)
    select(other)
    t.ok(f"{path}: the page's own title, artist and cover", shows(id, "Nattog", "Ada Vik", "red"), player())
    t.ok(f"{path}: Next and Previous, as the page takes both", row(id).get("takes") == ["nexttrack", "previoustrack"], row(id))
    t.ok(f"{path}: the cover asked for once, the smallest that does, with no cookie", covers() == [(f"/red.png?{path}96", None)], ASKED)

    # Behind another tab. The row stays through the quiet between the two.
    seen, _ = watch(lambda: player(act="next"), seconds=4)
    t.ok(f"{path}: Next, behind another tab", shows(id, "Morild", "Bo Lie", "green") and "nexttrack by hand" in calls(id), [player(), calls(id)])
    t.ok(f"{path}: and it plays", until(lambda: tab(id).get("noisy"), within=6) and calls(id).endswith("ok"), calls(id))
    t.ok(f"{path}: its row never went", len(seen) > 20 and all(id in tabs for _, tabs in seen), [at for at, tabs in seen if id not in tabs][:5])
    player(act="previous")
    t.ok(f"{path}: Previous", shows(id, "Nattog", "Ada Vik", "red") and "previoustrack" in calls(id), [player(), calls(id)])
    t.ok(f"{path}: a cover it has had is not asked for again", covers() == [(f"/red.png?{path}96", None), (f"/green.png?{path}96", None)], ASKED)

    # Paused from the row, WebKit holds its media: Next plays the next one.
    until(lambda: tab(id).get("noisy"), within=6)
    player(act="still")
    t.ok(f"{path}: paused from the row", until(lambda: player()["stilled"] and not player()["noisy"], within=8), player())
    time.sleep(0.5)
    player(act="next")
    t.ok(f"{path}: Next while paused plays the next one",
         until(lambda: player()["noisy"] and not player()["stilled"], within=8) and shows(id, "Morild", "Bo Lie", "green"), [player(), calls(id)])
    t.ok(f"{path}: and nothing is left held", sv.ev(id, "a.paused") is False, calls(id))

    # From another space.
    sv.cmd({"do": "space", "action": "go", "index": 2})
    time.sleep(1.5)
    t.ok(f"{path}: its row from another space", shows(id, "Morild", "Bo Lie", "green"), player())
    player(act="next")
    t.ok(f"{path}: Next from another space", shows(id, "Tindesang", "Cato Moe", "blue") and
         until(lambda: player()["noisy"], within=6), player())
    sv.cmd({"do": "space", "action": "go", "index": 1})
    time.sleep(1.5)
    select(other)

    # The page takes no more: its button goes.
    sv.ev(id, "navigator.mediaSession.setActionHandler('nexttrack', null); 1")
    t.ok(f"{path}: Next goes with its handler", until(lambda: row(id).get("takes") == ["previoustrack"], within=4), row(id))
    sv.sp("close", id=id)
    t.ok(f"{path}: closed, its row goes", until(lambda: id not in player()["tabs"], within=4), player())


def main():
    make()
    sv.setup(**{"sidebar": True, "sidebar.player": True, "float.leave": True, "float.away": False, "spaces": True})
    sv.launch()
    sv.cmd({"do": "window"})
    time.sleep(1)
    sv.cmd({"do": "space", "action": "new", "name": "Other"})
    sv.cmd({"do": "space", "action": "go", "index": 1})
    time.sleep(1)
    other = flashes()
    tracks("reach", other)
    tracks("apart", other)


try:
    main()
finally:
    t.done()
    sv.finish()
    shutil.rmtree(FOLDER, ignore_errors=True)
sys.exit(1 if t.failed else 0)
