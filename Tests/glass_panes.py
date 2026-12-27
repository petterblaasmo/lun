#!/usr/bin/env python3
"""The window's glass isn't blurred under its pages, and looks as it did.

Build first (`./build.sh`), then `python3 Tests/glass_panes.py` (needs
Pillow). A hidden probe in a world of its own (split_view.py's harness), its
window staged far off every screen, with a made-up desktop laid under it for
the glass to blur (Bench "layershot", "behind").

In each layout the window is pictured twice, in light and in dark: with the
blur whole, as it was, and with a hole under each page (GlassPanes). The two
have to be the same picture, to a shade or two of 255. What is no page keeps
the whole blur. Then ⌘S and a switch of space are followed frame by frame: a
hole is never past the page as it is seen.

How much of the window is blurred is printed for each layout. What that
saves is the window server's work and can't be measured here: it draws
nothing of a window that is on no screen.

GLASS_PANES_SHOTS=<folder> keeps the pictures.
"""
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402
from PIL import Image, ImageChops, ImageDraw  # noqa: E402

sv.use("glass-panes")
W, H = 1200, 780
SHOTS = os.environ.get("GLASS_PANES_SHOTS")
LOOKS = os.environ.get("GLASS_PANES_LOOKS", "light dark").split()
# How far the two pictures may be from each other, of 255.
NEAR = 2


class Page(BaseHTTPRequestHandler):
    """Two made-up pages, one light and one in a colour, that keep still."""

    def do_GET(self):
        name = self.path.strip("/") or "harbour"
        ground, ink, bar = {"harbour": ("#fff", "#1d2733", "#0b6e63")}.get(name, ("#fbf3e4", "#3a2a18", "#b4532a"))
        lines = "".join(f"<p>Berth {n}: tied up at {6 + n}:15, two on board, fenders out on the quay side.</p>" for n in range(1, 13))
        body = (f"<!doctype html><title>{name.title()} notes</title><style>body{{margin:0;background:{ground};color:{ink};"
                f"font:16px/1.6 -apple-system}}header{{background:{bar};color:#fff;padding:22px 40px;font-size:26px}}"
                f"main{{padding:16px 40px}}</style><header>{name.title()} notes</header><main>{lines}</main>").encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a): pass


served = ThreadingHTTPServer(("127.0.0.1", 0), Page)
threading.Thread(target=served.serve_forever, daemon=True).start()
BASE = f"http://127.0.0.1:{served.server_port}"
t = sv.T()
areas = []
moved = []


def desktop(path):
    """Hard edges and strong colours, the hardest thing to blur the same."""
    img = Image.new("RGB", (W, H), (24, 60, 140))
    draw = ImageDraw.Draw(img)
    for i, x in enumerate(range(0, W, 60)):
        draw.rectangle([x, 0, x + 29, H], fill=[(250, 250, 250), (10, 10, 20), (230, 60, 40), (250, 200, 40)][i % 4])
    for i, y in enumerate(range(0, H, 130)):
        draw.rectangle([0, y, W, y + 39], fill=[(20, 150, 90), (245, 245, 245), (60, 20, 90)][i % 3])
    for i in range(7):
        draw.ellipse([i * 190 - 60, (i * 233) % H - 80, i * 190 + 90, (i * 233) % H + 70], fill=(255, 120 + i * 15, 10))
    img.save(path)
    return path


def begin(sidebar=True, **strings):
    sv.setup(sidebar=sidebar, spaces=True, **{"window.glass": True, "layout.cards": True, "address.shown": bool(strings)})
    for key, value in strings.items():
        subprocess.run(["defaults", "write", sv.SUITE, key.replace("__", "."), "-string", value])
    os.makedirs(sv.SUPPORT, exist_ok=True)
    sv.launch()
    sv.cmd({"do": "resize", "width": W, "height": H, "steps": 1})
    # Not the bench's own "open": its tabs are never put in a split.
    tab = sv.sp("open", url=f"{BASE}/harbour")["resultID"]
    time.sleep(1.5)
    sv.cmd({"do": "select", "id": tab})
    time.sleep(0.5)
    # Staged off every screen; its pages draw from here on.
    sv.cmd({"do": "foldframes", "times": 2})
    time.sleep(0.5)
    return tab


def pair(name, count, wallpaper, look):
    """The window with its blur whole, then cut: the same picture."""
    path = f"{SHOTS or sv.SUPPORT}/{name}-{look}"
    # The window takes the appearance as it is pictured, and is a moment about it.
    sv.cmd({"do": "layershot", "path": path, "frames": 1, "stage": True, "appearance": look})
    time.sleep(1.2)
    got = sv.cmd({"do": "layershot", "path": path, "frames": 2, "every": 0.8, "stage": True, "wide": True, "real": True,
                  "appearance": look, "behind": wallpaper, "glass": "whole"})["frames"]
    whole, cut = (f["glass"][0] if f["glass"] else None for f in got)
    if whole is None:
        return t.ok(f"{name}, {look}: the window is glass", False, got)
    t.ok(f"{name}, {look}: whole to begin with", whole["holes"] == [] and abs(whole["blurred"] - 1) < 1e-6, whole)
    t.ok(f"{name}, {look}: {count or 'no'} hole{'' if count == 1 else 's'}", len(cut["holes"]) == count, cut)
    a, b = (Image.open(f["file"]).convert("RGBA") for f in got)
    apart = max(high for _, high in ImageChops.difference(a, b).getextrema())
    t.ok(f"{name}, {look}: the same picture ({apart} of 255 at most)", apart <= NEAR, apart)
    if look == LOOKS[0]:
        areas.append((name, count, cut["blurred"]))
    return a


def both(name, count, wallpaper, **ui):
    if ui:
        sv.cmd({"do": "ui", **ui})
        time.sleep(1.2)
    for look in LOOKS:
        sv.cmd({"do": "ui", "look": look})
        time.sleep(0.8)
        pair(name, count, wallpaper, look)


def inside(hole, page, by=0.0):
    return (hole[0] >= page[0] + by and hole[1] >= page[1] + by
            and hole[0] + hole[2] <= page[0] + page[2] - by and hole[1] + hole[3] <= page[1] + page[3] - by)


def slides(name, count=1):
    """⌘S away and back: the page as it is seen at each frame, and the holes.
    Of two pages only the one in front is followed, so of them no more than
    that there is no hole until both are still."""
    for press in sv.cmd({"do": "foldframes", "times": 2, "track": True, "span": 1.6, "rest": 0.6})["presses"]:
        way = "away" if not press["was"] else "back"
        track = [f for f in press["track"] if "slot" in f]
        out = [f for f in track for hole in f["holes"] if count == 1 and not inside(hole, f["slot"], 8)]
        t.ok(f"{name}, ⌘S {way}: no hole past the page, {len(track)} frames", len(track) > 20 and not out, out[:2])
        # Between where it stood and where it comes to stand. Few on a busy
        # Mac, or none: that some were seen at all is asked once, at the end.
        ends = track[0]["slot"], track[-1]["slot"]
        moving = [f for f in track if f["slot"] not in ends]
        moved.append(len(moving))
        t.ok(f"{name}, ⌘S {way}: whole as it moves, {len(moving)} frames", all(f["holes"] == [] for f in moving), [f["holes"] for f in moving][:3])
        t.ok(f"{name}, ⌘S {way}: cut again after", len(track[-1]["holes"]) == count, track[-1])


try:
    os.makedirs(SHOTS or sv.SUPPORT, exist_ok=True)
    wall = desktop(f"{SHOTS or '/tmp'}/glass-panes-desktop-{os.getpid()}.png")
    page = begin()

    # The pretend desktop is in the glass at all.
    shot = {"do": "layershot", "frames": 1, "stage": True, "wide": True, "real": True}
    plain, over = (Image.open(sv.cmd({**shot, "path": f"{sv.SUPPORT}/{n}", **more})["frames"][0]["file"]).convert("RGBA")
                   for n, more in (("plain", {}), ("over", {"behind": wall})))
    t.ok("the glass shows what is behind it", max(h for _, h in ImageChops.difference(plain, over).getextrema()) > 20)

    both("left-card", 1, wall)
    slides("a card")
    both("folded-card", 1, wall, folded=True)
    both("folded-peek", 1, wall, peek=True)
    both("left-edge", 1, wall, peek=False, folded=False, cards=False)
    slides("edge to edge")
    both("folded-edge", 1, wall, folded=True)
    both("right-card", 1, wall, folded=False, cards=True, side="right")
    both("right-edge", 1, wall, cards=False)
    sv.cmd({"do": "ui", "cards": True, "side": "left"})

    other = sv.sp("open", url=f"{BASE}/orchard")["resultID"]
    time.sleep(1.5)
    sv.sp("pair", id=other, **{"with": page}, side="right")
    time.sleep(1.5)
    both("two-pages", 2, wall)
    slides("two pages", 2)
    both("two-pages-edge", 2, wall, cards=False)
    sv.cmd({"do": "ui", "cards": True})

    # No page to lie under.
    both("settings", 0, wall, show="search://settings")
    sv.cmd({"do": "tiles", "action": "newtab"})
    time.sleep(1)
    both("blank-tab", 0, wall)

    t.ok("pages were seen on their way", sum(moved) > 10, moved)

    # One space's page fading into the next one's.
    near = sv.sp("open", url=f"{BASE}/harbour")["resultID"]
    time.sleep(1.5)
    sv.cmd({"do": "select", "id": near})
    time.sleep(0.5)
    sv.cmd({"do": "space", "action": "new", "name": "Orchard"})
    time.sleep(1)
    far = sv.sp("open", url=f"{BASE}/orchard")["resultID"]
    time.sleep(1.5)
    sv.cmd({"do": "select", "id": far})
    time.sleep(1.5)
    for index in (1, 2):
        seen = sv.cmd({"do": "layershot", "path": f"{sv.SUPPORT}/space", "frames": 50, "every": 1 / 60, "at": 1, "scale": 0.5,
                       "stage": True, "action": "space", "index": index})["frames"]
        t.ok(f"to space {index}: filmed on its way there", len({f["space"] for f in seen}) == 2, {f["space"] for f in seen})
        out = [f["glass"] for f in seen for g in f["glass"] for hole in g["holes"]
               if not any(inside(hole, p, 8) for p in g["pages"])]
        t.ok(f"to space {index}: no hole but under a page at rest", not out, out[:2])
        t.ok(f"to space {index}: whole as the page fades", any(g["holes"] == [] for f in seen for g in f["glass"]), len(seen))
    sv.quit()

    begin(address__place="page")
    both("rows-in-card", 1, wall)
    both("rows-folded", 1, wall, folded=True)
    sv.quit()

    begin(sidebar=False)
    both("tabs-on-top", 1, wall)
    both("tabs-on-top-edge", 1, wall, cards=False)

    print("\nblurred, of the window (all of it before):")
    for name, count, share in areas:
        print(f"  {name:18} {count} hole{' ' if count == 1 else 's'} {share * 100:5.1f} %")
finally:
    if not SHOTS:
        Path(f"/tmp/glass-panes-desktop-{os.getpid()}.png").unlink(missing_ok=True)
    t.done()
    sv.finish()
sys.exit(1 if t.failed else 0)
