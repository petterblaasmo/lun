#!/usr/bin/env python3
"""Where something lands behind the page glows once (Motion.warm).

Build first (`./build.sh`), then `python3 Tests/landings.py`. A hidden probe
in a world of its own, the column filmed through the bench's `layershot`. A
link opened behind the page: its new row takes the space's colour within a
quarter of a second and is back at the column's own ground within a second.
Two at once: both rows. Into a folded group: the heading. A tab sent to
another space: that space's button. (That a script's or an agent's tab doesn't
glow is LandingsTests'.) Needs Pillow.
"""
import sys
import time
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

sv.use("landings")
t = sv.T()


def film(name, **more):
    """[(ms, picture)], the last of them after everything has settled."""
    a = sv.cmd({"do": "layershot", "path": f"{sv.SUPPORT}/{name}", "stage": True, "real": True, "scale": 1,
                "appearance": "light", "frames": 40, "every": 0.02, "action": "land", "at": 1, **more})
    began = a["frames"][1]["t"]
    film = [(f["t"] - began, Image.open(f["file"]).convert("RGB")) for f in a["frames"] if "file" in f]
    time.sleep(0.6)
    b = sv.cmd({"do": "layershot", "path": f"{sv.SUPPORT}/{name}-rest", "stage": True, "real": True, "scale": 1,
                "appearance": "light", "frames": 1})
    return film, Image.open(b["frames"][0]["file"]).convert("RGB")


def off(a, b): return sum(abs(x - y) for x, y in zip(a, b))


def glow(film, rest, at):
    """How far the pixel `at` is from its colour at rest, picture by picture."""
    return [(ms, off(im.getpixel(at), rest.getpixel(at))) for ms, im in film]


def glows(label, film, rest, at, want=True):
    g = glow(film, rest, at)
    most = max(g, key=lambda p: p[1])
    if not want:
        t.ok(label, most[1] <= 6, g)
        return
    late = [d for ms, d in g if ms > 950]
    t.ok(f"{label}: it warms", most[1] >= 12 and most[0] <= 400, g)
    t.ok(f"{label}: …and is gone within a second", bool(late) and max(late) <= 4, g)


def row(id):
    """Where in the window a tab's row lies: read as the tab in front, then
    back to `home`."""
    sv.sp("select", id=id); time.sleep(0.7)
    live = sv.cmd({"do": "columnscroll"}).get("live")
    sv.sp("select", id=home); time.sleep(0.7)
    return live


def blank(live):
    """A spot in a row with nothing drawn on it: left of its icon."""
    return (13, round((live[0] + live[1]) / 2))


def newest(path): return [x["id"] for x in sv.cmd({"do": "tabs"})["tabs"] if x["url"].endswith(path)][-1]


try:
    sv.setup(**{"sidebar": True, "spaces": True, "tabs.groups": True}); sv.launch()
    sv.cmd({"do": "resize", "width": 1000, "height": 640, "steps": 1})
    sv.cmd({"do": "space", "action": "pick", "choice": "Blue"})
    sv.cmd({"do": "space", "action": "new", "name": "Work"}); time.sleep(0.6)
    sv.cmd({"do": "space", "action": "go", "index": 1}); time.sleep(0.8)
    away = sv.page("away")
    grouped = [sv.page("g1"), sv.page("g2")]
    home = sv.page("home")
    sv.cmd({"do": "group", "id": grouped[0], "new": True, "name": "Trip"})
    sv.cmd({"do": "group", "id": grouped[1], "name": "Trip"}); time.sleep(0.5)
    sv.sp("select", id=home); time.sleep(0.8)
    # The first film in a window lays it out: not one to read.
    film("warm-up", urls=[]); time.sleep(0.3)

    f, rest = film("row", urls=[f"{sv.BASE}/one"])
    one = newest("/one")
    glows("a link opened behind", f, rest, blank(row(one)))
    glows("…and not the row it came from", f, rest, blank(row(away)), want=False)

    f, rest = film("two", urls=[f"{sv.BASE}/two", f"{sv.BASE}/three"])
    for name in ("two", "three"): glows(f"two at once, {name}", f, rest, blank(row(newest(f"/{name}"))))

    # Nothing else moves for these two: whatever changes most is the glow.
    def warmest(film, rest, ys):
        return max(((x, y) for x in range(8, 240, 4) for y in ys), key=lambda p: max(d for _, d in glow(film, rest, p)))

    f, rest = film("space", id=one, index=2)
    glows("a tab sent to another space, its button", f, rest, warmest(f, rest, range(rest.height - 44, rest.height - 6, 4)))

    # From a page of the group's, so the link joins it; the group folded.
    sv.sp("select", id=grouped[0]); time.sleep(0.7)
    top = sv.cmd({"do": "columnscroll"})["live"][0]
    sv.cmd({"do": "group", "fold": True, "name": "Trip"}); time.sleep(0.9)
    f, rest = film("folded", urls=[f"{sv.BASE}/four"])
    heading = range(round(top) - 26, round(top) - 6, 4)
    glows("a link into a folded group, its heading", f, rest, warmest(f, rest, heading))
finally:
    t.done(); sv.finish()
sys.exit(1 if t.failed else 0)
