#!/usr/bin/env python3
"""A pin dragged stays where it was let go: over the next launch, in another
window and in every space, and nothing is shown on the way that won't hold.

Build first (`./build.sh`), then `python3 Tests/pins_land.py`. split_view.py's
harness: started hidden, nothing shown, everything removed afterwards. The
drags are a hand's, given to the row across the top ("strip") or the column
in a window of its own off every screen (Bench "layershot", as
column_carry.py). `--app PATH` runs another build, `--only NAME` one part.

- strip: pins of folders carried along the row across the top, where the
  folders aren't drawn but still hold the order;
- grid: the same with the pinned rows drawn as squares down the column;
- favourites: a space's own square carried among those every space shows,
  with Favorites on, and one of those carried out behind them;
- calledoff: a drag taken away or stopped with Escape moves and shares nothing;
- places: every pin of a row across the top put in every place;
- bounds: the same with Favorites off, which goes no further than it holds.
"""
import argparse
import struct
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

asked = argparse.ArgumentParser()
asked.add_argument("--app")
asked.add_argument("--only")
asked = asked.parse_args()
# Where it really is: started through a link, a copy runs under the path it
# points to, and split_view.py found none of its own to quit.
sv.APP = str(Path(asked.app or sv.APP).resolve())
sv.WEBKIT = sv.copy_apart.webkit(sv.APP)
sv.use("pins-land")
t = sv.T()
OUT = Path(sv.SUPPORT) / "frames"
# Where the column's squares begin, under the window's buttons and the address.
TOP = 92


def state(**f): return sv.sp("state", **f)
def names(st, ids): m = {x["id"]: x["url"].rsplit("/", 1)[-1] for x in st["tabs"]}; return "".join(m[i] for i in ids)
def pins(**f): st = state(**f); return names(st, st["pins"])
def rows(): st = state(); return names(st, st["listed"])
def shared(**f): st = state(**f); return names(st, st["everywhere"])
def id_of(name): return next(x["id"] for x in state()["tabs"] if x["url"].endswith("/" + name))
def pf(**f): return sv.cmd({"do": "pinfolder", **f})
def picked(action="state"): return sv.cmd({"do": "picked", "action": action})
def go(n): sv.cmd({"do": "space", "action": "go", "index": n}); time.sleep(0.8)


def folders():
    """Each pin in a folder, as its name and the folder's first letter."""
    st = state(); m = {x["id"]: x["url"].rsplit("/", 1)[-1] for x in st["tabs"]}
    return " ".join(sorted(m[i] + f[0] for i, f in picked()["folderOf"].items() if f))


def undo():
    picked("undo"); time.sleep(0.3)


def relaunch(**prefs):
    sv.sp("save"); sv.quit()
    for k, v in prefs.items(): subprocess.run(["defaults", "write", sv.SUITE, k, "-bool", "true" if v else "false"])
    sv.launch(); time.sleep(0.8)


def carry(points, **req):
    """A hand along `points`, six points a step, at rest a fifth of a second
    at each, let go at the last."""
    hand = [points[0]]
    for x, y in points[1:]:
        x0, y0 = hand[-1]
        n = max(1, int(max(abs(x - x0), abs(y - y0)) / 6))
        hand += [[x0 + (x - x0) * i / n, y0 + (y - y0) * i / n] for i in range(1, n + 1)]
        hand += [[x, y]] * 12
    OUT.mkdir(parents=True, exist_ok=True)
    got = sv.cmd({"do": "layershot", "path": str(OUT / "carry"), "stage": True, "scale": 1, "action": "carry",
                  "at": 20, "frames": min(300, len(hand) + 60), "hand": hand, **req})
    time.sleep(0.5)
    return got


def pin(id, **f): return sv.cmd({"do": "pin", "id": id, **f})


def along(name, places):
    """A pin carried `places` along the row across the top (36 wide, 2 apart)."""
    return carry([[18, 16], [18 + 38 * places + (6 if places > 0 else -6), 16]], strip=True, wide=True, row=id_of(name))


def cells(count, tiles):
    """The middle of each square in the column's grid (SideBar.pinCells),
    from the column's top left."""
    OUT.mkdir(parents=True, exist_ok=True)
    shot = sv.cmd({"do": "layershot", "path": str(OUT / "width"), "stage": True, "column": True, "scale": 1, "frames": 1})
    room = struct.unpack(">I", Path(shot["frames"][0]["file"]).read_bytes()[16:20])[0] - 16
    least, tallest = (48, 52) if tiles else (32, 32)
    fits = int((room + 6) / (least + 6)); most = min(4, max(1, fits))
    lines = -(-count // most); base, extra = divmod(count, lines)
    per = [base + 1 if n < extra else base for n in range(lines)]
    slots = [max(n, min(3, fits)) for n in per] if lines == 1 else per
    widths = [(room - (n - 1) * 6) / n for n in slots]
    height = min(tallest, *widths)
    return [[8 + col * (widths[line] + 6) + widths[line] / 2, TOP + line * (height + 6) + height / 2]
            for line, n in enumerate(per) for col in range(n)]


def across(name, to, tiles=False, by=None, **req):
    """A square carried onto the place of another in the grid."""
    row = pins() if by is None else by
    at = cells(len(row), tiles)
    return carry([at[row.index(name)], at[to]], column=True, **req)


def holds(what, order, inside=None):
    """The pins in `order`, now, in another window and after a relaunch."""
    t.ok(f"{what}: {order}", pins() == order, pins())
    if inside is not None: t.ok(f"{what}: in folders: {inside or 'none'}", folders() == inside, folders())
    relaunch()
    t.ok(f"{what}: the same at the next launch", pins() == order, pins())
    if inside is not None: t.ok(f"{what}: …folders too", folders() == inside, folders())


def foldered(**prefs):
    """a, Work holding b and c, d, Home holding e and f, g: made down the
    column, where folders are."""
    sv.setup(sidebar=True, splitView=True, **{"pins.list": True, "tabs.groups": False}); sv.launch()
    made = {name: sv.page(name) for name in "abcdefg"}
    for name in "abcdefg": pf(action="pin", id=made[name])
    pf(action="new", name="Work", id=made["b"]); pf(action="move", id=made["c"], folder="Work")
    pf(action="new", name="Home", id=made["e"]); pf(action="move", id=made["f"], folder="Home")
    pf(action="carry", name="Work", over=made["a"]); pf(action="carry", name="Home", over=made["d"])
    front = sv.page("front"); sv.sp("select", id=front)


def strip():
    foldered()
    sv.cmd({"do": "settings", "set": "tabs.layout", "value": "top"}); time.sleep(0.4)
    t.ok("strip: a, Work (b c), d, Home (e f), g", pins() == "abcdefg" and folders() == "bW cW eH fH", (pins(), folders()))
    along("b", 2)
    t.ok("strip: b out of Work, past d", pins() == "acdbefg" and folders() == "cW eH fH", (pins(), folders()))
    undo()
    t.ok("strip: ⌘Z: b in Work again, where it was", pins() == "abcdefg" and folders() == "bW cW eH fH", (pins(), folders()))
    along("b", 2)
    holds("strip: b out of Work again", "acdbefg", "cW eH fH")
    sv.cmd({"do": "windows", "action": "new"}); time.sleep(1.2)
    t.ok("strip: another window has it there", pins(window=2) == "acdbefg", pins(window=2))
    relaunch()
    along("g", -1)
    holds("strip: g let go between Home's two joins it", "acdbegf", "cW eH fH gH")
    along("g", 1)
    holds("strip: moved within Home it stays in it", "acdbefg", "cW eH fH gH")
    along("c", 5)
    holds("strip: c past Home, Work left empty", "adbefgc", "eH fH gH")
    # Two picked, one out of Home, carried by the other: both go.
    sv.sp("pick", ids=[id_of("a"), id_of("e")]); along("a", 6)
    holds("strip: a and e picked, past c together", "dbfgcae", "fH gH")


def places():
    """Every pin to every place, let go there as an extension or a drag puts
    it: in the order asked for, which is the one the next launch has."""
    foldered()
    sv.cmd({"do": "settings", "set": "tabs.layout", "value": "top"}); time.sleep(0.4)
    off = []
    for turn, name in enumerate("abcdefg"):
        # The places in an order of its own for each, so every pin ends up
        # somewhere else than it began.
        for step in range(7):
            to = (3 * step + turn + 5) % 7
            was = pins(); want = was.replace(name, ""); want = want[:to] + name + want[to:]
            sv.sp("move", id=id_of(name), to=to)
            if pins() != want: off.append((was, name, to, pins()))
        left = pins(), folders()
        relaunch()
        t.ok(f"places: {name} everywhere, then the next launch: {left}", (pins(), folders()) == left, (pins(), folders()))
    t.ok("places: every pin to every place, 49 moves", not off, off[:6])


def grid():
    foldered(); relaunch(**{"pins.list": False})
    t.ok("grid: the rows drawn as squares, in their folders' order", pins() == "abcdefg" and folders() == "bW cW eH fH", (pins(), folders()))
    across("b", 6)
    t.ok("grid: b over every other, to the end", pins() == "acdefgb" and folders() == "cW eH fH", (pins(), folders()))
    undo()
    t.ok("grid: ⌘Z: back in Work", pins() == "abcdefg" and folders() == "bW cW eH fH", (pins(), folders()))
    across("b", 3)
    holds("grid: b past d", "acdbefg", "cW eH fH")


def squares(favourites):
    """s and u in every space, x and y this space's own; a second space."""
    sv.setup(sidebar=True, spaces=True, splitView=True, **{"pins.shared": True, "pins.list": True, "pins.favorites": favourites, "tabs.groups": False}); sv.launch()
    made = {name: sv.page(name) for name in "suxy"}
    # Pin makes a row with Favorites on; made a square after.
    for name in "suxy": pin(made[name], listed=False); pin(made[name], listed=False)
    for name in "su": pin(made[name], everywhere=True); time.sleep(0.4)
    front = sv.page("front"); sv.sp("select", id=front)
    sv.cmd({"do": "space", "action": "new", "name": "Two"}); time.sleep(1); go(1)


def elsewhere():
    go(2); there = pins(); go(1); return there


def favourites():
    squares(True)
    t.ok("favourites: s and u everywhere, x and y here", pins() == "suxy" and shared() == "su" and rows() == "", (pins(), shared(), rows()))
    before = {x["url"]: x["id"] for x in state()["tabs"]}
    across("y", 1, tiles=True)
    t.ok("favourites: y let go between s and u is one, there", pins() == "syux" and shared() == "syu", (pins(), shared()))
    t.ok("favourites: the other space has it there", elsewhere() == "syu", elsewhere())
    across("s", 3, tiles=True)
    t.ok("favourites: s carried behind x goes last of them", pins() == "yusx" and shared() == "yus", (pins(), shared()))
    undo()
    t.ok("favourites: ⌘Z: s first again", pins() == "syux" and shared() == "syu", (pins(), shared()))
    holds("favourites", "syux")
    t.ok("favourites: …and the other space", shared() == "syu" and elsewhere() == "syu", (shared(), elsewhere()))
    # Another window on the same space, and ⌘Z.
    sv.cmd({"do": "windows", "action": "new"}); time.sleep(1.2)
    theirs = {x["url"]: x["id"] for x in state(window=2)["tabs"] if x["id"] in state(window=2)["pins"]}
    across("x", 0, tiles=True)
    t.ok("favourites: x let go first", pins() == "xsyu" and shared() == "xsyu", (pins(), shared()))
    t.ok("favourites: the other window follows", pins(window=2) == "xsyu" and shared(window=2) == "xsyu", (pins(window=2), shared(window=2)))
    undo()
    t.ok("favourites: ⌘Z: x this space's own again", pins() == "syux" and shared() == "syu", (pins(), shared()))
    now = {x["url"]: x["id"] for x in state(window=2)["tabs"] if x["id"] in state(window=2)["pins"]}
    t.ok("favourites: ⌘Z: the other window too, each tab the one it was", pins(window=2) == "syux" and shared(window=2) == "syu" and now == theirs, (pins(window=2), shared(window=2)))
    t.ok("favourites: ⌘Z: the other space without x, the rest there", elsewhere() == "syu", elsewhere())
    holds("favourites: ⌘Z", "syux")
    # Right after the last of them: this space's own.
    y = id_of("y"); pin(y, everywhere=False); time.sleep(0.5)
    t.ok("favourites: y this space's own again", pins() == "suyx" and shared() == "su", (pins(), shared()))
    across("x", 2, tiles=True)
    t.ok("favourites: right after the last one, still this space's", pins() == "suxy" and shared() == "su", (pins(), shared()))
    # A row of this space's, dropped among them.
    r = sv.page("r"); pin(r); pin(r, at=1, listed=False); time.sleep(0.4)
    t.ok("favourites: a row let go among them is one", pins() == "sruxy" and shared() == "sru", (pins(), shared()))
    undo()
    t.ok("favourites: ⌘Z: a row of this space's again", pins() == "suxyr" and shared() == "su" and rows() == "r", (pins(), shared(), rows()))


def calledoff():
    """A space's own square over the favourites when the drag is taken away
    (its look changing under the hand, the next press: CarryGuard) or stopped
    with Escape (across the top, the only place Escape stops a pin's drag),
    in the grid, across the top and as a row."""
    squares(True)
    def same(what, order="suxy", everywhere="su"):
        now = pins(), shared(), elsewhere()
        t.ok(f"calledoff: {what}: nothing moved or shared", now == (order, everywhere, everywhere), now)
    across("y", 1, tiles=True, calledOff=True); same("a square over the favourites")
    across("y", 2, tiles=True, calledOff=True); same("a square over its neighbour")
    across("s", 1, tiles=True, calledOff=True); same("a favourite over another")
    across("y", 1, tiles=True)
    t.ok("calledoff: let go there after, it is one", pins() == "syux" and shared() == "syu", (pins(), shared()))
    undo(); same("⌘Z of that")
    sv.cmd({"do": "settings", "set": "tabs.layout", "value": "top"}); time.sleep(0.4)
    for how in ("calledOff", "escape"):
        carry([[18, 16], [18 - 38 * 2 - 6, 16]], strip=True, wide=True, row=id_of("y"), **{how: True})
        same(f"across the top, {how}")
    sv.cmd({"do": "settings", "set": "tabs.layout", "value": "left"}); time.sleep(0.4)
    # Each goes first of the rows.
    for name in "yx": pin(id_of(name), listed=True)
    time.sleep(0.4); was = pins(), rows()
    t.ok("calledoff: x and y as rows", was == ("suxy", "xy"), was)
    for up in (20, 34, 84):
        carry([[60, 16], [60, 16 - up]], column=True, row=id_of("y"), calledOff=True)
        same(f"a row {up} up"); t.ok("calledoff: …still a row", rows() == "xy", rows())


def bounds():
    squares(False)
    across("y", 0)
    t.ok("bounds: y carried onto s stops behind u", pins() == "suyx" and shared() == "su", (pins(), shared()))
    across("s", 3)
    t.ok("bounds: s carried onto the last stops at u", pins() == "usyx" and shared() == "us", (pins(), shared()))
    holds("bounds", "usyx")


PARTS = [strip, places, grid, favourites, calledoff, bounds]
try:
    for part in PARTS:
        # Each part starts a copy of its own: the one before is quit first.
        if asked.only in (None, part.__name__): part(); sv.quit()
finally:
    sv.finish()
    left = sv.ran & sv.running()
    t.ok("every copy it started has quit", bool(sv.ran) and not left, (sv.ran, left)); t.done()
sys.exit(1 if t.failed else 0)
