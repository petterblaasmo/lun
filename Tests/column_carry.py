#!/usr/bin/env python3
"""A row carried up and down the column, or a tab along the top, pictured
frame by frame, in a hidden probe.

Build first (`./build.sh`), then `python3 Tests/column_carry.py` (needs
Pillow and numpy). split_view.py's harness: started hidden, nothing shown, everything
removed afterwards. Bench "layershot" with "column" hosts the column in a
borderless window of its own, staged off every screen where it is drawn at
the display's pace and nobody sees it, as ColumnDragPaceTests hosts it
("strip": the row across the top, as RowCarryTests hosts it); a hand
("carry") presses a row, carries it a step every sixtieth of a second and
lets go, while the layers are pictured each frame. Each row's mark is
painted a colour of its own ("paint", "paintTabs", "paintFolders"), so a
picture says where every row is; the ghost showing where the carried one
would land wears its colour faded.

`--kind` picks the rows:

- loose: eight tabs in no group (the default);
- pinned: eight pins kept as rows;
- folders: eight pinned rows, three of them in a folder, each row carried
  to every other line;
- heads: two empty pin folders' headings among six pinned rows, each
  carried to every line;
- group: tab groups on, four tabs in a group and four loose under it,
  carried within it, into it and out of it;
- tall: the same with 120 more tabs in the group above those four, so that
  only what is in sight of it is drawn (SideBar.groupRows);
- strip: eight tabs across the top.

Checked, for every row carried to every other place:

- it lands where the gap was shown when it was let go;
- it lands where it was carried;
- it stays under the hand: at rest, exactly where it was picked up from
  the hand; moving, never more than the hand's last three steps behind (a
  picture can come before the frame that draws them);
- the other rows glide out of its way, never most of a place in one frame,
  and none moves when it is let go.

Each row is carried to a place and then back from wherever it landed, so
every pair is carried both ways; a carry that leaves the rows out of order
starts the kind over. Printed at the end, per kind: carries, how many
landed off the gap shown (`gapMissed`) or off the place carried to
(`landMissed`), the worst lag behind the hand at rest and moving, the most
another row moved in a frame while held, and the most any moved once let
go (`settle`).

`--groups` with tab groups on (loose); `--text-size XL` with the Mac's text
size larger, as Lun is told it (MacTextSize), so its taller rows are the ones
carried; `--app PATH` runs another build.
`--table FROM TO` prints the frames of one carry instead, after the carries
of any `--first FROM TO`; `--out DIR` keeps
the pictures; `--scale 2` pictures them at the screen's scale;
`--appearance dark`; `--pairs N` carries only the first N pairs.
"""
import argparse
import json
import os
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import split_view as sv  # noqa: E402

try:
    import numpy as np
    from PIL import Image
except ImportError:
    sys.exit("column_carry needs Pillow and numpy (python3 -m pip install pillow numpy)")

sv.use("column-carry")
t = sv.T()
COLOURS = [(0.90, 0.10, 0.10), (0.05, 0.65, 0.15), (0.10, 0.25, 0.95), (0.95, 0.60, 0.00),
           (0.65, 0.10, 0.80), (0.00, 0.70, 0.75), (0.95, 0.10, 0.60), (0.45, 0.30, 0.10),
           (0.55, 0.85, 0.10), (0.10, 0.10, 0.45)]
NAMES = ["one", "two", "three", "four", "five", "six", "seven", "eight"]
OUT = Path(sv.SUPPORT) / "frames"
SCALE = 1
APPEARANCE = "light"
TEXT_SIZE = ""
# How far the hand goes each sixtieth of a second, in points: down the
# column, and along the top, where a tab is three or four rows long.
STEP = 2.5
ACROSS = 7.5
# How far a mark reaches along the run, in points: a sixteen-point icon,
# and its soft edge.
MARK = 20


def pf(**f):
    return sv.cmd({"do": "pinfolder", **f})


class Kind:
    """The rows one kind carries: how they are made, painted and read."""
    name = "loose"
    across = False

    def __init__(self, groups=False):
        self.groups = groups
        self.paint = {}      # tab id -> colour index
        self.folders = {}    # folder name -> colour index

    def prefs(self):
        return {"sidebar": True, "tabs.groups": self.groups}

    def world(self):
        """What the probe starts on, written before it does."""

    def make(self):
        made = [sv.page(n) for n in NAMES]
        for x in sv.sp("state")["tabs"]:
            if x["blank"]:
                sv.sp("close", id=x["id"])
        sv.sp("select", id=made[0])
        self.paint = {id: n for n, id in enumerate(made)}
        return made

    def shot(self):
        req = {"paintTabs": [[id, *COLOURS[n]] for id, n in self.paint.items()],
               "paintFolders": [[name, *COLOURS[n]] for name, n in self.folders.items()]}
        if self.across:
            req.update(strip=True, wide=True)
        else:
            req.update(column=True)
        return req

    def carried(self, n):
        """Only rows carry here: the headings painted are read, not lifted."""
        return True

    def opens(self, to):
        """Whether line `to` is an open folder's heading with lines in it:
        a row let go over its middle goes in last (PinTree.place), so to
        land just under it, a row is carried onto the line after it."""
        return False


class Pinned(Kind):
    name = "pinned"

    def prefs(self):
        return {"sidebar": True, "pins.list": True, "pins.folders": False, "tabs.groups": False}

    def make(self):
        made = super().make()
        for id in made:
            sv.cmd({"do": "pin", "id": id, "listed": True})
        # Something not pinned in front: a pin in front is drawn otherwise.
        sv.sp("select", id=sv.page("front"))
        return made


class Folders(Kind):
    name = "folders"

    def prefs(self):
        return {"sidebar": True, "pins.list": True, "pins.folders": True, "tabs.groups": False}

    def make(self):
        made = super().make()
        for id in made:
            pf(action="pin", id=id)
        pf(action="new", name="Reading", id=made[3])
        pf(action="move", id=made[4], folder="Reading", anchor=made[3], after=True)
        pf(action="move", id=made[5], folder="Reading", anchor=made[4], after=True)
        sv.sp("select", id=sv.page("front"))
        self.folders = {"Reading": 8}
        return made

    def carried(self, n):
        return n != 8

    def opens(self, to):
        lines = pf(action="state")["lines"]
        return (to + 1 < len(lines) and lines[to][0] == "folder" and not lines[to][3]
                and lines[to + 1][1] > lines[to][1])


class Heads(Folders):
    name = "heads"

    def make(self):
        made = Kind.make(self)
        for id in made[:6]:
            pf(action="pin", id=id)
        for id in made[6:]:
            sv.sp("close", id=id)
        self.paint = {id: n for n, id in enumerate(made[:6])}
        # Empty, so that a heading carried is one line, as a row is.
        pf(action="new", name="Reading")
        pf(action="new", name="Later")
        sv.sp("select", id=sv.page("front"))
        self.folders = {"Reading": 8, "Later": 9}
        return made

    def carried(self, n):
        return n in (8, 9)


class Grouped(Kind):
    name = "group"

    def prefs(self):
        return {"sidebar": True, "tabs.groups": True}

    def make(self):
        made = super().make()
        sv.cmd({"do": "group", "id": made[2], "new": True, "name": "Reading"})
        for id in made[3:6]:
            sv.cmd({"do": "group", "id": id, "name": "Reading"})
        return made


class Tall(Grouped):
    name = "tall"

    def world(self):
        group = str(uuid.UUID(int=7)).upper()
        tabs = [{"url": f"{sv.BASE}/more{n}", "title": f"more {n}", "groupID": group} for n in range(120)]
        tabs += [{"url": f"{sv.BASE}/{name}", "title": name, **({"groupID": group} if n < 4 else {})}
                 for n, name in enumerate(NAMES)]
        os.makedirs(sv.SUPPORT, exist_ok=True)
        with open(f"{sv.SUPPORT}/session.json", "w") as f:
            json.dump({"tabs": tabs, "active": 120 + 5, "groups": [{"id": group, "name": "Reading", "collapsed": False}]}, f)

    def make(self):
        tabs = sv.cmd({"do": "tabs"})["tabs"][-len(NAMES):]
        self.paint = {tab["id"]: n for n, tab in enumerate(tabs)}
        made = list(self.paint)
        # Each opened once, the one the window came up on last: a tab never
        # opened is drawn faint, its mark too.
        for id in made[:5] + made[6:] + [made[5]]:
            sv.sp("select", id=id)
            time.sleep(0.3)
        return made


class Strip(Kind):
    name = "strip"
    across = True

    def prefs(self):
        return {"sidebar": False, "tabs.groups": False}


KINDS = {k.name: k for k in (Kind, Pinned, Folders, Heads, Grouped, Tall, Strip)}


def shoot(kind, path, frames, **req):
    return sv.cmd({"do": "layershot", "path": str(path), "frames": frames, "stage": True,
                   "scale": SCALE, "appearance": APPEARANCE, **kind.shot(), **req})


def picture(file):
    """The picture the right way up: its window's layer is drawn from the
    bottom."""
    return Image.open(file).convert("RGB").transpose(Image.FLIP_TOP_BOTTOM)


def marks(file, scale, across):
    """Each painted mark's leading edge, in points from the window's top
    (across the top: its left), and how many of its pixels were seen:
    solid, a row's own; faded, the ghost's."""
    px = np.asarray(picture(file), dtype=np.float32) / 255
    # Down the column, the marks lie in its first 110 points; across the
    # top, the run is read lying down.
    px = px.transpose(1, 0, 2) if across else px[:, : int(110 * scale)]
    least = max(3, int(5 * scale))
    found = {}
    solid_any = np.zeros(px.shape[:2], dtype=bool)
    solids = []
    for c in COLOURS:
        near = np.abs(px - np.array(c, dtype=np.float32)).sum(axis=2) < 0.12
        solids.append(near)
        solid_any |= near
    for n, c in enumerate(COLOURS):
        # The ghost's mark is drawn at 0.6 over a grey of its own: the
        # colour, faded towards one grey on every channel.
        greys = (px - 0.6 * np.array(c, dtype=np.float32)) / 0.4
        faded = (greys.max(axis=2) - greys.min(axis=2) < 0.1) & (greys.min(axis=2) > -0.05) & (greys.max(axis=2) < 1.05)
        for what, hits in (("row", solids[n]), ("ghost", faded & ~solid_any)):
            per_line = hits.sum(axis=1)
            # A line of a mark, not the soft edge of another's.
            lines = np.nonzero(per_line >= least)[0]
            if len(lines):
                found[(n, what)] = (lines[0] / scale, int(per_line[lines].sum()))
    return found


def at_rest(kind, name):
    """Each painted row's leading edge and size, in the order drawn: the
    last of a few frames, half a second on, once the paint is in."""
    first = shoot(kind, OUT / name, 30)
    scale = first["scale"]
    m = marks(first["frames"][-1]["file"], scale, kind.across)
    seen = sorted((m[(n, "row")][0], n, m[(n, "row")][1]) for n in kind.paint_all if (n, "row") in m)
    return scale, [n for _, n, _ in seen], {n: (y, full) for y, n, full in seen}


def carry(kind, scale, rows, at, to, name, hold=36, after=36):
    """Line `at` carried to where line `to` stands, a little past its
    middle the way it goes, held, and let go: the frames, read. `rows`:
    each line's colour and leading edge, in order. Held long enough for
    the others' glide (Motion.settle, a 0.3 s spring) to come to rest:
    let go sooner, the end of it was counted as moving when let go."""
    lead = [y for _, y in rows]
    a0 = lead[at] + (30 if kind.across else 8)
    # Past the middle of the line it goes to, the way it goes: up, in the
    # top third of it, where a folder's heading puts it before the folder.
    a1 = lead[to] + (30 if kind.across else 8) + (6 if to > at else -9)
    if to > at and kind.opens(to):
        # In the upper half of the line under the heading: before it.
        a1 = lead[to + 1] + 2
    other = 14 if kind.across else 70
    steps = max(1, int(abs(a1 - a0) / (ACROSS if kind.across else STEP)))
    track = [a0] + [a0 + (a1 - a0) * (i / steps) for i in range(1, steps + 1)] + [a1] * hold
    hand = [[a, other] if kind.across else [other, a] for a in track]
    shot = shoot(kind, OUT / name, len(hand) + after, action="carry", hand=hand)
    hands = shot["hands"]
    axis = 1 if kind.across else 2
    frames = []
    for f in shot["frames"]:
        m = marks(f["file"], scale, kind.across) if "file" in f else {}
        sent = [h for h in hands if h[0] <= f["t"]]
        frames.append({"t": f["t"], "ms": f.get("ms", 0), "hand": sent[-1][axis] if sent else None,
                       "moved": len(sent) >= 2 and sent[-1][axis] != sent[-2][axis],
                       "down": len(sent), "released": len(sent) == len(hands),
                       "rows": {n: m[(n, "row")] for n in range(len(COLOURS)) if (n, "row") in m},
                       "ghost": m.get((rows[at][0], "ghost"))})
    return frames


def whole(n, full):
    """Row n's mark seen whole in a frame: not under the carried row."""
    return lambda f: n in f["rows"] and f["rows"][n][1] >= full[n] * 0.8


def gap_of(frame, at, lead, order, held=()):
    """Where the gap stands among the other lines: the first of them a
    place further on than its place among them would be. The ghost lies
    under the carried row once the hand rests on it, so it is read from the
    lines around it, one hidden under the carried row where it was last
    seen; with none seen, from the ghost."""
    carried = order[at]
    seen = dict(frame["rows"])
    for n in order:
        if n != carried and n not in seen:
            last = [f["rows"][n] for f in held if n in f["rows"]]
            if last:
                seen[n] = last[-1]
    others = sorted(y for n, (y, _) in seen.items() if n != carried and n in order)
    if len(others) == len(lead) - 1:
        for i, y in enumerate(others):
            if abs(y - lead[i + 1]) < abs(y - lead[i]):
                return i
        return len(others)
    if frame["ghost"] is not None:
        return sum(1 for y in others if y < frame["ghost"][0])
    return None


def read(frames, at, full, lead, order):
    """What a carry did: the gap shown when let go, where it landed, how
    far the carried mark kept from the hand, the most any other moved in a
    frame while it was held, and how far any moved once it was let go."""
    carried = order[at]
    held = [f for f in frames if f["down"] >= 2 and not f["released"]]
    last = held[-1]
    gap = gap_of(last, at, lead, order, held)
    # Pressed a few points past its mark's leading edge (carry): kept there.
    base = -(30 if KIND.across else 8)
    rest, moving = 0.0, 0.0
    for f in held[1:]:
        if carried not in f["rows"]:
            continue
        off = abs(f["rows"][carried][0] - f["hand"] - base)
        if f["moved"]:
            moving = max(moving, off)
        else:
            rest = max(rest, off)
    step = 0.0

    def clear(n, f):
        # Seen whole and not under the carried row: where the two lie
        # across each other their colours blend, and a third row's colour
        # was read there for a frame, hundreds of points from its own.
        own = f["rows"].get(carried)
        return whole(n, full)(f) and (own is None or abs(f["rows"][n][0] - own[0]) >= MARK)
    for p, q in zip(held, held[1:]):
        for n in order:
            if n != carried and clear(n, p) and clear(n, q):
                step = max(step, abs(q["rows"][n][0] - p["rows"][n][0]))
    # Each row where it was last seen whole while the carry lasted, and
    # where it is once all is still.
    released = [f for f in frames if f["released"]]
    settle = 0.0
    landed = None
    if released:
        end = released[-1]
        for n in order:
            seen = [f for f in held if n != carried and whole(n, full)(f)]
            if seen and whole(n, full)(end):
                settle = max(settle, abs(end["rows"][n][0] - seen[-1]["rows"][n][0]))
        drawn = sorted((y, n) for n, (y, _) in end["rows"].items() if n in order)
        if len(drawn) == len(order):
            landed = [n for _, n in drawn].index(carried)
    drawn = {n: y for n, (y, _) in released[-1]["rows"].items() if n in order} if released else {}
    return {"gap": gap, "landed": landed, "rest": rest, "moving": moving, "step": step, "settle": settle,
            # Where each line stands once all is still, for the next carry.
            "order": sorted(drawn, key=drawn.get) if len(drawn) == len(order) else None, "drawn": drawn}


def table(frames, at, order):
    carried = order[at]
    cols = [n for n in order if n != carried]
    print("| frame | ms | hand | carried − hand | ghost | " + " | ".join(f"row {n}" for n in cols) + " |")
    print("|" + "---|" * (5 + len(cols)))
    for i, f in enumerate(frames):
        if f["hand"] is None:
            continue
        own = f["rows"].get(carried)
        off = None if own is None else own[0] - f["hand"]
        cells = ["–" if n not in f["rows"] else f"{f['rows'][n][0]:.1f}" for n in cols]
        g = f["ghost"]
        print(f"| {i} | {f['t']} | {f['hand']:.1f} | {'–' if off is None else f'{off:.1f}'} | "
              f"{'–' if g is None else f'{g[0]:.1f}'} | " + " | ".join(cells) + (" | let go" if f["released"] else " |"))


KIND = Kind()


def start(kind):
    """The kind's rows made afresh, painted and read at rest."""
    sv.setup(**kind.prefs())
    kind.world()
    sv.launch()
    # Made after the setup, which clears the world's folder it lies in.
    os.makedirs(OUT, exist_ok=True)
    kind.make()
    if TEXT_SIZE:
        sv.cmd({"do": "ui", "textSize": TEXT_SIZE})
        time.sleep(0.8)
    kind.paint_all = sorted(set(kind.paint.values()) | set(kind.folders.values()))
    scale, order, at = at_rest(kind, "start")
    t.ok(f"{kind.name}: every row's mark is seen", len(order) == len(kind.paint_all), order)
    return scale, order, at


def main():
    global OUT, SCALE, APPEARANCE, TEXT_SIZE, KIND
    ap = argparse.ArgumentParser()
    ap.add_argument("--kind", default="loose", choices=sorted(KINDS))
    ap.add_argument("--table", nargs=2, type=int, metavar=("FROM", "TO"))
    ap.add_argument("--first", nargs=2, type=int, metavar=("FROM", "TO"), action="append", default=[])
    ap.add_argument("--out")
    ap.add_argument("--scale", type=float, default=1)
    ap.add_argument("--appearance", default="light")
    ap.add_argument("--text-size", default="", help="a word macOS has for one: L, XL, AX1…")
    ap.add_argument("--groups", action="store_true")
    ap.add_argument("--pairs", type=int, default=0)
    ap.add_argument("--app", help="another build of Lun.app, such as a copy of main's")
    args = ap.parse_args()
    if args.app:
        sv.APP = str(Path(args.app).resolve())
    OUT = Path(args.out) if args.out else OUT
    SCALE, APPEARANCE, TEXT_SIZE = args.scale, args.appearance, args.text_size
    KIND = KINDS[args.kind](groups=args.groups)
    try:
        scale, order, rest = start(KIND)
        if len(order) != len(KIND.paint_all):
            return
        full = {n: rest[n][1] for n in order}
        # Each line's leading edge as it stands now, by its colour.
        pos = {n: rest[n][0] for n in order}
        if args.table:
            for a, b in args.first:
                seen = read(carry(KIND, scale, [(n, pos[n]) for n in order], a, b, f"first-{a}-{b}"),
                            a, full, [pos[n] for n in order], order)
                order, pos = seen["order"], seen["drawn"]
                print("first", a, b, "→", order)
            a, b = args.table
            frames = carry(KIND, scale, [(n, pos[n]) for n in order], a, b, f"carry-{a}-{b}")
            table(frames, a, order)
            print(json.dumps(read(frames, a, full, [pos[n] for n in order], order)))
            print("picture ms, median:", sorted(f["ms"] for f in frames)[len(frames) // 2])
            return
        pairs = [(a, b) for a in range(len(order)) for b in range(a + 1, len(order))
                 if KIND.carried(order[a]) or KIND.carried(order[b])]
        if args.pairs:
            pairs = pairs[: args.pairs]
        worst = {"rest": 0.0, "moving": 0.0, "step": 0.0, "settle": 0.0}
        carries = gap_missed = land_missed = restarts = untaken = 0
        original = list(order)
        # Most of a place in one frame is a jump: twelve points of a row's
        # thirty-two, and as much of a tab across the top.
        places = sorted(q - p for p, q in zip(sorted(pos.values()), sorted(pos.values())[1:]))
        glide = 12 * places[len(places) // 2] / 32
        for a, b in pairs:
            # Down to b, then back from wherever it landed; or, for a
            # heading carried, the line at b carried up to a.
            frm, to = (a, b) if KIND.carried(original[a]) else (b, a)
            for leg in range(2):
                now = order
                if not KIND.carried(now[frm]):
                    break
                lead = [pos[n] for n in now]
                frames = carry(KIND, scale, [(n, pos[n]) for n in now], frm, to, f"carry-{a}-{b}-{leg}")
                seen = read(frames, frm, full, lead, now)
                if seen["landed"] == frm and seen["rest"] > places[len(places) // 2] / 2:
                    # The press never took it: it stayed where it was, a
                    # place or more from the hand. Seen along the top, on
                    # every build: once one press doesn't take, none does
                    # until the probe is started again. Started again and
                    # carried once more, counted apart.
                    untaken += 1
                    sv.quit()
                    scale, order, rest = start(KIND)
                    pos = {n: rest[n][0] for n in order}
                    if order != now:
                        break
                    frames = carry(KIND, scale, [(n, pos[n]) for n in now], frm, to, f"carry-{a}-{b}-{leg}")
                    seen = read(frames, frm, full, lead, now)
                carries += 1
                for k in worst:
                    worst[k] = max(worst[k], seen[k])
                if seen["gap"] != seen["landed"]:
                    gap_missed += 1
                if seen["landed"] != to:
                    land_missed += 1
                name = f"{now[frm]}: {frm}→{to}"
                t.ok(f"{name}: lands where the gap was shown", seen["gap"] == seen["landed"],
                     f"gap shown at {seen['gap']}, landed at {seen['landed']}")
                t.ok(f"{name}: lands where it was carried", seen["landed"] == to, f"landed at {seen['landed']}")
                pace = ACROSS if KIND.across else STEP
                t.ok(f"{name}: under the hand", seen["rest"] <= 0.5 and seen["moving"] <= 3 * pace + 0.5,
                     f"{seen['rest']:.1f} pt at rest, {seen['moving']:.1f} pt moving")
                t.ok(f"{name}: the others glide", seen["step"] <= glide, f"{seen['step']:.1f} pt in a frame")
                t.ok(f"{name}: nothing else moves when let go", seen["settle"] <= 0.5, f"{seen['settle']:.1f} pt")
                if seen["order"] is None:
                    break
                order = seen["order"]
                pos = seen["drawn"]
                # Back from wherever it landed to where it was.
                frm, to = seen["landed"], frm
                if frm == to:
                    break
            if order != original or any(abs(pos[n] - rest[n][0]) > 1 for n in order):
                # Out of order, out of place or some row unseen: the kind
                # made afresh.
                restarts += 1
                sv.quit()
                scale, order, rest = start(KIND)
                pos = {n: rest[n][0] for n in order}
                original = list(order)
        print(json.dumps({"kind": KIND.name, "carries": carries, "gapMissed": gap_missed,
                          "landMissed": land_missed, "restarts": restarts, "untaken": untaken, **worst}))
    finally:
        t.done()
        sv.finish()


if __name__ == "__main__":
    main()
    sys.exit(1 if t.failed else 0)
