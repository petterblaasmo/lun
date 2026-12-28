#!/usr/bin/env python3
"""The Library over the column (#1236), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/library_panel.py`.
It uses the split suite's harness: started hidden in a world of its own, no
window shown or brought forward, everything removed afterwards.

The world has three spaces with tabs and bookmarks in folders; its Downloads
folder gets a few made-up pictures and files, the downloads list some of
them, and the archive a few tabs closed by you and by Lun, with a group put
away among them. The Library is then opened on each of its places, the
Archive in a tab, and a file comes in slowly. LUN_PICTURES keeps a picture of
the window with each, light and dark, one of the column before it opens and
one with it half in. LIBRARY_BEFORE=1 takes only the first, and LUN_APP=<path
to a Lun.app> runs it against another build; with ARCHIVE_BEFORE=1 the
archive holds what 0.6.14 would have in it, the tabs Lun closed.
"""
import http.server
import json
import os
import struct
import sys
import threading
import time
import uuid
import zlib
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("library-panel")
t = sv.T()
PICTURES = os.environ.get("LUN_PICTURES")
BEFORE = os.environ.get("LIBRARY_BEFORE") == "1"
ARCHIVE_BEFORE = os.environ.get("ARCHIVE_BEFORE") == "1"
if os.environ.get("LUN_APP"): sv.APP = os.environ["LUN_APP"]

SPACES = [("Work", 1), ("Home", 4), ("Reading", 6)]
TABS = [("Roadmap", "plan.example", (232, 116, 59)), ("Inbox", "mail.example", (91, 141, 239)),
        ("Design review", "design.example", (155, 107, 224)), ("Release notes", "notes.example", (87, 167, 115)),
        ("Analytics", "stats.example", (217, 164, 65))]
node = lambda **f: {"id": str(uuid.uuid4()).upper(), **f}
BOOKMARKS = [
    node(title="Design", children=[node(title="Colour system", url="https://design.example/colour"),
                                   node(title="Type scale", url="https://notes.example/type")]),
    node(title="Travel", children=[node(title="Trail map", url="https://maps.example/trail")]),
    node(title="Project plan", url="https://plan.example/plan"),
    node(title="Weekly numbers", url="https://stats.example/week"),
    node(title="Morning briefing", url="https://mail.example/today"),
]


class Slow(http.server.BaseHTTPRequestHandler):
    """A file that gets two thirds of the way and waits there."""
    def do_GET(self):
        size = 3_000_000
        self.send_response(200)
        self.send_header("Content-Type", "application/zip")
        self.send_header("Content-Disposition", 'attachment; filename="Photos.zip"')
        self.send_header("Content-Length", str(size)); self.end_headers()
        try:
            self.wfile.write(b"x" * (size * 2 // 3)); self.wfile.flush(); time.sleep(60)
        except OSError:
            pass

    def log_message(self, *_): pass


def png(path, width, height, top, bottom):
    """A picture of a soft gradient from `top` to `bottom` (RGB), made here."""
    rows = bytearray()
    for y in range(height):
        f = y / (height - 1)
        r, g, b = (int(top[i] + (bottom[i] - top[i]) * f) for i in range(3))
        rows += b"\x00" + bytes((r, g, b)) * width
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))


REFERENCE = datetime(2001, 1, 1, tzinfo=timezone.utc)


def world():
    sv.setup(sidebar=True, spaces=True, **{"tabs.groups": True})
    folder = f"{sv.SUPPORT}/Downloads"
    os.makedirs(folder, exist_ok=True)
    now = datetime.now(timezone.utc)
    pictures = [("Lake at dawn.png", (250, 196, 140), (92, 120, 190)), ("Forest.png", (190, 222, 170), (40, 96, 70)),
                ("Dunes.png", (252, 226, 180), (206, 132, 82)), ("Night sky.png", (60, 70, 130), (12, 14, 40)),
                ("Coast.png", (190, 228, 240), (40, 120, 160)), ("Meadow.png", (236, 240, 190), (110, 160, 80))]
    for name, top, bottom in pictures:
        png(f"{folder}/{name}", 320, 240, top, bottom)
    for name in ("Quarterly report.pdf", "Slides.key", "Archive.zip", "Notes.txt"):
        Path(f"{folder}/{name}").write_bytes(b"probe")
    kept = []
    for i, (name, site) in enumerate([("Quarterly report.pdf", "docs.example"), ("Lake at dawn.png", "photos.example"),
                                       ("Archive.zip", "files.example")]):
        date = now - timedelta(minutes=5 + 40 * i)
        kept.append({"name": name, "from": site, "path": f"{folder}/{name}",
                     "date": (date - REFERENCE).total_seconds()})
    json.dump(kept, open(f"{sv.SUPPORT}/downloads.json", "w"))
    # Hours ago, and whether you closed it or Lun did.
    tabs = [("Morning briefing", "https://news.example/today", 0.2, True), ("Project plan", "https://docs.example/plan", 0.6, False),
            ("Trail map", "https://maps.example/trail", 1.5, True), ("Weekend recipes", "https://cook.example/weekend", 25, False),
            ("Weekly numbers", "https://stats.example/week", 26, True), ("Type scale", "https://notes.example/type", 27, True),
            ("Release notes", "https://lunbrowser.com/releases", 74, False)]
    archive = [{"id": str(uuid.uuid4()).upper(), "url": url, "title": title, **({"yours": True} if yours else {}),
                "closed": (now - timedelta(hours=ago)).strftime("%Y-%m-%dT%H:%M:%SZ")}
               for title, url, ago, yours in tabs if not (yours and ARCHIVE_BEFORE)]
    json.dump(archive, open(f"{sv.SUPPORT}/archive.json", "w"))
    trip = str(uuid.uuid4()).upper()
    json.dump([{"id": trip, "name": "Trip to Odda", "space": sv.FIRST_SPACE.upper(),
                "at": (now - timedelta(hours=1) - REFERENCE).total_seconds(),
                "shape": {"active": -1, "splits": [], "groups": [{"id": trip, "name": "Trip to Odda", "collapsed": False, "colour": 4}],
                          "tabs": [{"url": f"https://{host}.example/", "title": title, "groupID": trip, "muted": False}
                                   for host, title in (("stay", "Where to stay"), ("boat", "Boat times"), ("maps", "Trail map"))]}}],
              open(f"{sv.SUPPORT}/put-away-groups.json", "w"))
    json.dump(BOOKMARKS, open(f"{sv.SUPPORT}/bookmarks.json", "w"))
    os.makedirs(f"{sv.SUPPORT}/icons", exist_ok=True)
    for _, host, rgb in TABS + [("", "maps.example", (64, 156, 140)), ("", "news.example", (200, 80, 80)),
                                ("", "docs.example", (70, 110, 200)), ("", "cook.example", (222, 150, 60))]:
        png(f"{sv.SUPPORT}/icons/{host}.png", 32, 32, rgb, rgb)
    ids = [sv.FIRST_SPACE.upper()] + [str(uuid.uuid4()).upper() for _ in SPACES[1:]]
    json.dump([{"id": i, "name": name, "colour": colour, "sharesSignIns": True} for i, (name, colour) in zip(ids, SPACES)],
              open(f"{sv.SUPPORT}/spaces.json", "w"))
    for k, i in enumerate(ids):
        json.dump({"tabs": [{"url": f"https://{host}/", "title": title} for title, host, _ in TABS[k:]] , "active": 0},
                  open(f"{sv.SUPPORT}/" + ("session.json" if k == 0 else f"session-{i}.json"), "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 900, "height": 620, "steps": 1}); time.sleep(1)


def picture(name):
    if not PICTURES: return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.8)
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True,
                "paint": [[c / 255 for c in rgb] for _, _, rgb in TABS]})
    sv.cmd({"do": "ui", "look": "light"})


try:
    world()
    picture("library-closed")
    if not BEFORE:
        sv.cmd({"do": "ui", "libraryPlace": "downloads", "libraryAt": 0.45})
        picture("library-half")
        for place in ("bookmarks", "downloads", "media", "archive"):
            sv.cmd({"do": "ui", "libraryPlace": place, "library": True}); time.sleep(1.5)
            picture(f"library-{place}")
        sv.cmd({"do": "ui", "library": False}); time.sleep(0.5)
        away = sv.cmd({"do": "group"})["putAway"]
        t.ok("the group put away was read", away == ["Trip to Odda"], away)
        sv.cmd({"do": "ui", "archive": True}); time.sleep(1.5)
        picture("archive-page")
        sv.cmd({"do": "ui", "archive": False}); time.sleep(0.5)
        # A file coming in, two thirds of the way: the ring round the door.
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Slow)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        sv.cmd({"do": "open", "url": f"http://127.0.0.1:{server.server_port}/Photos.zip"}); time.sleep(3)
        picture("library-coming")
        t.ok("the probe ran each place", True)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
