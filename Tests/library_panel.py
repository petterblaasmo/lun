#!/usr/bin/env python3
"""The Library over the column (#1236), in a hidden probe.

Build first (`./build.sh`), then `/usr/bin/python3 Tests/library_panel.py`.
It uses the split suite's harness: started hidden in a world of its own, no
window shown or brought forward, everything removed afterwards.

The world's Downloads folder gets a few made-up pictures and files, the
downloads list some of them, and the archive a few tabs; the Library is
then opened on each of its places. LUN_PICTURES keeps a picture of the
window with each, light and dark, and one of the column before it opens.
LIBRARY_BEFORE=1 takes only that one, for a build without the Library.
"""
import json
import os
import struct
import sys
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
    sv.setup(sidebar=True)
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
    tabs = [("Morning briefing", "https://news.example/today"), ("Project plan", "https://docs.example/plan"),
            ("Weekend recipes", "https://cook.example/weekend"), ("Trail map", "https://maps.example/trail"),
            ("Release notes", "https://lunbrowser.com/releases")]
    archive = [{"id": str(uuid.uuid4()).upper(), "url": url, "title": title,
                "closed": (now - timedelta(hours=3 * i + 1)).strftime("%Y-%m-%dT%H:%M:%SZ")}
               for i, (title, url) in enumerate(tabs)]
    json.dump(archive, open(f"{sv.SUPPORT}/archive.json", "w"))
    sv.launch()
    sv.cmd({"do": "resize", "width": 900, "height": 620, "steps": 1})
    sv.page("page")


def picture(name):
    if not PICTURES: return
    os.makedirs(PICTURES, exist_ok=True)
    for look in ("light", "dark"):
        sv.cmd({"do": "ui", "look": look}); time.sleep(0.8)
        sv.cmd({"do": "layershot", "path": f"{PICTURES}/{name}-{look}", "frames": 1, "stage": True})
    sv.cmd({"do": "ui", "look": "light"})


try:
    world()
    picture("library-closed")
    if not BEFORE:
        for place in ("media", "downloads", "archive"):
            sv.cmd({"do": "ui", "libraryPlace": place, "library": True}); time.sleep(1.5)
            picture(f"library-{place}")
        sv.cmd({"do": "ui", "library": False}); time.sleep(0.5)
        t.ok("the probe ran each place", True)
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
